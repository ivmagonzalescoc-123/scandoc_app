import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../services/page_changes.dart';
import '../state/documents_store.dart';
import 'page_grid.dart';

enum _View {
  slide('Slide'),
  both('Side by side'),
  changes('Changes');

  const _View(this.label);

  final String label;
}

/// A page next to its original scan. It follows every change to [page] while it
/// is open.
class PageCompare extends StatefulWidget {
  const PageCompare({super.key, required this.page, required this.onClose});

  final ScanPage page;
  final VoidCallback onClose;

  @override
  State<PageCompare> createState() => _PageCompareState();
}

class _PageCompareState extends State<PageCompare> {
  // With only another crop, there is nothing to see in the other views.
  late _View _view = _onlyCropped(widget.page) ? _View.both : _View.slide;
  double _split = 0.5;
  final _zoom = TransformationController();

  // Kept until the next ones are ready, so nothing flashes during an edit.
  Uint8List? _before;
  PageChanges? _changes;
  String? _changesOf;
  int _turn = 0;
  bool _failed = false;

  static bool _onlyCropped(ScanPage page) => PageEdits(
        filter: page.edits.filter,
        brightness: page.edits.brightness,
        contrast: page.edits.contrast,
        sharpness: page.edits.sharpness,
        marks: page.edits.marks,
      ).isNone;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(PageCompare old) {
    super.didUpdateWidget(old);
    final page = widget.page;
    if (old.page.file == page.file && old.page.original == page.original) return;
    final sameBefore = old.page.original == page.original && old.page.edits.corners == page.edits.corners;
    if (old.page.id != page.id) {
      _zoom.value = Matrix4.identity();
      _changes = null;
    }
    if (!sameBefore) _before = null;
    _load();
  }

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final turn = ++_turn;
    final page = widget.page, store = context.read<DocumentsStore>();
    _failed = false;
    if (page.edits.isNone) return;
    try {
      final before = _before ?? await store.pageBefore(page);
      if (!mounted || turn != _turn) return;
      setState(() => _before = before);
      if (_view != _View.changes || _changesOf == page.file) return;
      final changes = await store.pageChanges(before, page);
      if (!mounted || turn != _turn) return;
      setState(() {
        _changes = changes;
        _changesOf = page.file;
      });
    } catch (_) {
      if (mounted && turn == _turn) setState(() => _failed = true);
    }
  }

  void _show(_View view) {
    setState(() => _view = view);
    _zoom.value = Matrix4.identity();
    if (view == _View.changes) _load();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: Colors.black,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
              child: Row(
                children: [
                  Expanded(
                    child: SegmentedButton<_View>(
                      showSelectedIcon: false,
                      style: const ButtonStyle(
                        visualDensity: VisualDensity.compact,
                        padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 6)),
                      ),
                      segments: [
                        for (final v in _View.values)
                          ButtonSegment(
                            value: v,
                            label: FittedBox(fit: BoxFit.scaleDown, child: Text(v.label, maxLines: 1)),
                          ),
                      ],
                      selected: {_view},
                      onSelectionChanged: (v) => _show(v.single),
                    ),
                  ),
                  IconButton(onPressed: widget.onClose, icon: const Icon(Icons.close), tooltip: 'Stop comparing'),
                ],
              ),
            ),
            Expanded(child: _content()),
          ],
        ),
      );

  Widget _content() {
    final page = widget.page;
    if (page.edits.isNone) {
      return const _Note('This is still the original page. Use a tool below, and the difference shows here.');
    }
    if (_failed) return const _Note('These pictures could not be opened.');
    final before = _before;
    if (before == null) return const Center(child: CircularProgressIndicator());
    return switch (_view) {
      _View.slide => _slide(before),
      _View.both => _both(),
      _View.changes => _marked(),
    };
  }

  Widget _turned(Widget picture) => RotatedBox(quarterTurns: widget.page.rotation ~/ 90, child: picture);

  /// Decoded no larger than it can be seen.
  Widget _picture(ImageProvider image, {double zoom = 1}) => _turned(LayoutBuilder(
        builder: (context, box) {
          final seen = box.maxWidth * MediaQuery.devicePixelRatioOf(context) * zoom;
          return Image(
            image: ResizeImage(image, width: math.max(1, seen.ceil()), policy: ResizeImagePolicy.fit),
            fit: BoxFit.contain,
            width: double.infinity,
            height: double.infinity,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined, color: Colors.white54, size: 48),
          );
        },
      ));

  ImageProvider _file(String path) => FileImage(context.read<DocumentsStore>().storage.resolve(path));

  Widget _slide(Uint8List before) => LayoutBuilder(
        builder: (_, box) {
          final place = fitPage(widget.page, Rect.fromLTWH(12, 0, box.maxWidth - 24, box.maxHeight));
          final at = place.left + place.width * _split;
          void move(double x) => setState(() => _split = ((x - place.left) / place.width).clamp(0.0, 1.0));
          void nudge(double by) => setState(() => _split = (_split + by).clamp(0.0, 1.0));
          String percent(double v) => '${(v.clamp(0.0, 1.0) * 100).round()}% original';
          return Semantics(
            slider: true,
            label: 'Original on the left, edited page on the right',
            value: percent(_split),
            increasedValue: percent(_split + 0.1),
            decreasedValue: percent(_split - 0.1),
            onIncrease: () => nudge(0.1),
            onDecrease: () => nudge(-0.1),
            child: GestureDetector(
              key: const ValueKey('compare'),
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => move(d.localPosition.dx),
              onHorizontalDragUpdate: (d) => move(d.localPosition.dx),
              child: Stack(
                children: [
                  Positioned.fromRect(rect: place, child: _picture(_file(widget.page.file))),
                  Positioned.fromRect(
                    rect: place,
                    child: const Align(alignment: Alignment.topRight, child: _Tag('Now')),
                  ),
                  Positioned.fromRect(
                    rect: place,
                    child: ClipRect(
                      clipper: _LeftPart(_split),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          _picture(MemoryImage(before)),
                          const Align(alignment: Alignment.topLeft, child: _Tag('Original')),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    left: at - 1,
                    top: place.top,
                    width: 2,
                    height: place.height,
                    child: const ColoredBox(color: Colors.white),
                  ),
                  Positioned(
                    left: at - 20,
                    top: place.center.dy - 20,
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        boxShadow: [BoxShadow(color: Colors.black38, blurRadius: 6)],
                      ),
                      child: const Icon(Icons.swap_horiz, color: Colors.black87),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );

  /// The untouched scan, so another crop shows as well. Both zoom together.
  Widget _both() {
    final page = widget.page;
    Widget side(String tag, String file) => Expanded(
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Stack(
              fit: StackFit.expand,
              children: [
                InteractiveViewer(
                  transformationController: _zoom,
                  maxScale: 6,
                  child: _picture(_file(file), zoom: 2),
                ),
                Align(alignment: Alignment.topLeft, child: _Tag(tag)),
              ],
            ),
          ),
        );
    final turned = page.rotation % 180 != 0;
    final wide = turned ? page.height > page.width : page.width > page.height;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Flex(
        direction: wide ? Axis.vertical : Axis.horizontal,
        children: [side('Original', page.original), side('Now', page.file)],
      ),
    );
  }

  Widget _marked() {
    final changes = _changes;
    if (changes == null) return const Center(child: CircularProgressIndicator());
    final share = changes.share * 100;
    return Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: InteractiveViewer(
              transformationController: _zoom,
              maxScale: 6,
              child: _picture(MemoryImage(changes.picture), zoom: 2),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 14,
            runSpacing: 4,
            children: [
              if (share < 0.05)
                Text(_onlyCropped(widget.page) ? 'Only the crop changed' : 'Hardly any difference', style: _small)
              else ...[
                const _Key(addedColor, 'Added or darker'),
                const _Key(removedColor, 'Removed or lighter'),
                Text('${share < 1 ? 'Less than 1' : share.round()}% of the page changed', style: _small),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

const _small = TextStyle(fontSize: 13, color: Colors.white);

class _LeftPart extends CustomClipper<Rect> {
  const _LeftPart(this.part);

  final double part;

  @override
  Rect getClip(Size size) => Rect.fromLTWH(0, 0, size.width * part, size.height);

  @override
  bool shouldReclip(_LeftPart old) => old.part != part;
}

class _Tag extends StatelessWidget {
  const _Tag(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.all(8),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(20)),
        child: Text(text, style: _small),
      );
}

class _Key extends StatelessWidget {
  const _Key(this.color, this.text);

  final int color;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(
              color: Color(color),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: Colors.white70),
            ),
          ),
          const SizedBox(width: 6),
          Text(text, style: _small),
        ],
      );
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
        ),
      );
}
