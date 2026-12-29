import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../services/marks.dart';
import '../state/documents_store.dart';
import '../state/membership_store.dart';
import '../theme.dart';
import '../widgets/attach_image.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import 'signature_screen.dart';

/// What someone wants to do first.
enum MarkupStart { draw, sign, image }

enum _Tool { move, pen, highlight }

const _markers = [0xFFFFF176, 0xFFB9F6CA, 0xFFFFC1E3, 0xFFB3E5FC];
const _markerNames = ['Yellow', 'Green', 'Pink', 'Blue'];

/// Fingers that only pinch turn a little too. A mark goes along after this.
const _slackAngle = 5 * math.pi / 180;

/// This close to upright or sideways, a mark becomes exactly that.
const _snapAngle = 3 * math.pi / 180;

/// Draw, highlight, type, sign and put images on a page. Pops with its marks, or null if
/// cancelled.
class MarkupScreen extends StatefulWidget {
  const MarkupScreen({super.key, required this.page, this.start = MarkupStart.draw, this.pageCount = 1});

  final ScanPage page;

  final MarkupStart start;

  /// How many pages get what is added here.
  final int pageCount;

  @override
  State<MarkupScreen> createState() => _MarkupScreenState();
}

class _MarkupScreenState extends State<MarkupScreen> {
  late List<Mark> _marks = widget.page.edits.marks;
  final List<List<Mark>> _undo = [];
  late final Future<Uint8List> _image = _open();

  Future<Uint8List> _open() async {
    final image = await context.read<DocumentsStore>().pageWithoutMarks(widget.page);
    await openPictures(widget.page.edits.marks);
    return image;
  }

  late _Tool _tool = widget.start == MarkupStart.draw ? _Tool.pen : _Tool.move;
  int _ink = inkColors.first.$1, _marker = _markers.first;
  double _thickness = 0.004;
  int? _selected;

  // The line being drawn, and the finger drawing it.
  List<double>? _line;
  int? _finger;

  // Where a finger went down: a move is only recognised some way further, by
  // then often outside a small text.
  Offset? _down;
  Offset? _last;
  double _startSize = 0, _startTilt = 0;

  // How far two fingers turned before the mark went along, once it does.
  double? _slack;

  // The fingers on the page, and whether Undo already has the marks from
  // before them: it takes back all they did at once.
  final Set<int> _touching = {};
  bool _remembered = false;

  @override
  void initState() {
    super.initState();
    if (widget.start == MarkupStart.draw) return;
    _image.then((_) {
      if (mounted) widget.start == MarkupStart.sign ? _addSignature() : _addImage();
    }, onError: (_) {}); // The page itself says that it could not be opened.
  }

  bool get _changed => _undo.isNotEmpty;

  /// So that new text reads upright on a rotated page.
  int get _turns => (4 - widget.page.rotation ~/ 90) % 4;

  void _remember() => _undo.add(_marks);

  void _change(int index, Mark mark) => _marks = [..._marks]..[index] = mark;

  void _undoLast() => setState(() {
        _marks = _undo.removeLast();
        _selected = null;
      });

  // ---------------------------------------------------------------- Drawing

  Mark _drawn(List<double> line) => Mark(
        type: _tool == _Tool.pen ? MarkType.pen : MarkType.highlight,
        color: _tool == _Tool.pen ? _ink : _marker,
        size: _tool == _Tool.pen ? _thickness : _thickness * 5,
        strokes: [line],
      );

  void _addPoint(Offset at, Size box) {
    final x = (at.dx / box.width).clamp(0.0, 1.0), y = (at.dy / box.height).clamp(0.0, 1.0);
    setState(() => _line = [...?_line, x, y]);
  }

  void _finishLine() {
    final line = _line;
    if (line == null) return;
    setState(() {
      _remember();
      _marks = [..._marks, _drawn(line)];
      _line = null;
      _finger = null;
    });
  }

  // ------------------------------------------------------- Text, signatures

  int? _markAt(Offset at, Size box) {
    for (var i = _marks.length - 1; i >= 0; i--) {
      if (_marks[i].isPlaced && _isOn(_marks[i], at, box)) return i;
    }
    return null;
  }

  static bool _isOn(Mark mark, Offset at, Size box) {
    final size = placedSize(mark, box);
    final from = at - Offset(mark.x * box.width, mark.y * box.height);
    // Seen from the mark itself, which may be turned.
    final cos = math.cos(mark.angle), sin = math.sin(mark.angle);
    return (from.dx * cos + from.dy * sin).abs() < size.width / 2 + 14 &&
        (from.dy * cos - from.dx * sin).abs() < size.height / 2 + 14;
  }

  void _place(Mark mark) => setState(() {
        _remember();
        _marks = [..._marks, mark];
        _selected = _marks.length - 1;
        _tool = _Tool.move;
      });

  void _startMove(ScaleStartDetails d, Size box) {
    final down = _down;
    _down = null;
    // Adding or lifting a finger halfway goes on with the same mark.
    final two = d.pointerCount > 1;
    final same = down == null || (two && _selected != null);
    // Two fingers are often beside a small signature, with it in the middle.
    if (!same) setState(() => _selected = _markAt(down, box) ?? (two ? _markAt(d.localFocalPoint, box) : null));
    if (_selected == null) return;
    _last = same || two ? d.localFocalPoint : down;
    _startSize = _marks[_selected!].size;
    _startTilt = _marks[_selected!].tilt;
    _slack = null;
  }

  void _move(ScaleUpdateDetails d, Size box) {
    final i = _selected, last = _last;
    if (i == null || last == null) return;
    final mark = _marks[i], by = d.localFocalPoint - last, two = d.pointerCount > 1;
    final size = two ? _limit(mark, _startSize * d.scale) : mark.size;
    final (tilt, straight) = two ? _turned(d.rotation) : (mark.tilt, false);
    if (by == Offset.zero && size == mark.size && tilt == mark.tilt) return;
    if (straight && tilt != mark.tilt) HapticFeedback.selectionClick();
    setState(() {
      if (!_remembered) _remember();
      _remembered = true;
      _last = d.localFocalPoint;
      _change(
        i,
        mark.copyWith(
          x: (mark.x + by.dx / box.width).clamp(0.0, 1.0),
          y: (mark.y + by.dy / box.height).clamp(0.0, 1.0),
          size: size,
          tilt: tilt,
        ),
      );
    });
  }

  /// The tilt after two fingers turned by [rotation], and whether it was made
  /// straight.
  (double, bool) _turned(double rotation) {
    const quarter = math.pi / 2;
    // From -180 to 180 degrees: Flutter's own number can be a whole turn off.
    final by = (rotation + 2 * quarter) % (4 * quarter) - 2 * quarter;
    if (_slack == null && by.abs() > _slackAngle) _slack = _slackAngle * by.sign;
    if (_slack == null) return (_startTilt, false);
    final tilt = (_startTilt + by - _slack!) % (4 * quarter);
    final nearest = (tilt / quarter).round();
    return (tilt - nearest * quarter).abs() < _snapAngle ? (nearest % 4 * quarter, true) : (tilt, false);
  }

  void _lift(PointerEvent e) {
    _touching.remove(e.pointer);
    _down = null;
    if (e.pointer == _finger) _finishLine();
  }

  double _limit(Mark mark, double size) =>
      switch (mark.type) {
        MarkType.text => size.clamp(0.008, 0.15),
        // The smallest ID photo on the largest paper.
        MarkType.picture => size.clamp(0.03, 1.0),
        _ => size.clamp(0.05, 1.0),
      };

  void _resize(double by) => setState(() {
        _remember();
        final mark = _marks[_selected!];
        _change(_selected!, mark.copyWith(size: _limit(mark, mark.size * by)));
      });

  void _deleteSelected() => setState(() {
        _remember();
        _marks = [..._marks]..removeAt(_selected!);
        _selected = null;
      });

  Future<void> _editText() async {
    final i = _selected!;
    final text = (await promptText(context, title: 'Text', initial: _marks[i].text, multiline: true))?.trim();
    if (text == null || text.isEmpty || !mounted) return;
    setState(() {
      _remember();
      _change(i, _marks[i].copyWith(text: text));
    });
  }

  Future<void> _addText() async {
    final text = (await promptText(context, title: 'Text', initial: '', multiline: true))?.trim();
    if (text == null || text.isEmpty || !mounted) return;
    _place(Mark(type: MarkType.text, color: _ink, size: 0.022, text: text, turns: _turns));
  }

  Future<void> _addSignature() async {
    final storage = context.read<DocumentsStore>().storage;
    var saved = await storage.loadSignatures();
    if (!mounted) return;

    Signature? chosen;
    var draw = saved.isEmpty;
    if (!draw) {
      final pick = await showGlassSheet<int>(
        context,
        title: 'Signature',
        builder: (_) => [
          StatefulBuilder(
            builder: (sheet, refresh) => Column(
              children: [
                for (final (i, signature) in saved.indexed)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            button: true,
                            label: 'Use signature ${i + 1}',
                            child: InkWell(
                              borderRadius: BorderRadius.circular(16),
                              onTap: () => Navigator.pop(sheet, i),
                              child: Ink(
                                height: 84,
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: CustomPaint(painter: SignaturePreview(signature)),
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Delete signature ${i + 1}',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () async {
                            final ok = await confirm(
                              sheet,
                              title: 'Delete this signature?',
                              body: 'Pages you already signed stay signed.',
                              action: 'Delete',
                              destructive: true,
                            );
                            if (!ok) return;
                            saved = [...saved]..removeAt(i);
                            await storage.saveSignatures(saved);
                            if (sheet.mounted) refresh(() {});
                          },
                        ),
                      ],
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: OutlinedButton.icon(
                    onPressed: () => Navigator.pop(sheet, -1),
                    icon: const Icon(Icons.draw_outlined),
                    label: const Text('Draw a new signature'),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
      if (pick == null || !mounted) return;
      draw = pick < 0;
      if (!draw) chosen = saved[pick];
    }
    if (draw) {
      final result = await Navigator.of(context).push(
        MaterialPageRoute<NewSignature>(fullscreenDialog: true, builder: (_) => const SignatureScreen()),
      );
      if (result == null || !mounted) return;
      chosen = result.signature;
      if (result.save) await storage.saveSignatures([chosen, ...saved]);
      if (!mounted) return;
    }
    _place(Mark(
      type: MarkType.signature,
      color: chosen!.color,
      size: 0.26,
      strokes: chosen.strokes,
      ink: chosen.ink,
      turns: _turns,
    ));
  }

  /// An ID photo or ID card that was made in ScanDoc, or any other picture. Only
  /// for Premium: an ad opens this screen for drawing and signing.
  Future<void> _addImage() => requirePremium(context, 'Attaching images', _attach);

  Future<void> _attach() async {
    final chosen = await chooseAttachment(context);
    if (chosen == null || !mounted) return;
    final mark = Mark(
      type: MarkType.picture,
      color: 0xFF000000,
      size: chosen.width,
      picture: chosen.picture,
      turns: _turns,
    );
    try {
      await openPictures([mark]);
      if (mounted) _place(mark);
    } catch (e) {
      if (mounted) showMessage(context, 'Could not open the image', '$e');
    }
  }

  // ----------------------------------------------------------------- Screen

  @override
  Widget build(BuildContext context) => PopScope<List<Mark>>(
        canPop: !_changed,
        onPopInvokedWithResult: (popped, _) async {
          if (popped) return;
          final navigator = Navigator.of(context);
          final leave = await confirm(
            context,
            title: 'Leave without saving?',
            body: 'What you added to this page will be lost.',
            action: 'Leave',
            destructive: true,
            cancel: 'Keep editing',
          );
          if (leave) navigator.pop();
        },
        child: Theme(
          data: darkTheme,
          child: Scaffold(
            backgroundColor: Colors.black,
            appBar: AppBar(
              backgroundColor: Colors.black,
              title: Text(widget.pageCount == 1 ? 'Draw and sign' : 'Goes on all ${widget.pageCount} pages'),
              actions: [
                IconButton(
                  onPressed: _changed ? _undoLast : null,
                  icon: const Icon(Icons.undo),
                  tooltip: 'Undo',
                ),
                TextButton(
                  onPressed: _changed ? () => Navigator.of(context).pop(_marks) : null,
                  child: const Text('Save'),
                ),
              ],
            ),
            body: Column(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: FutureBuilder<Uint8List>(
                      future: _image,
                      builder: (_, image) => image.hasError
                          ? const Center(child: Text('This page could not be opened.'))
                          : image.hasData
                              ? _canvas(image.data!)
                              : const Center(child: CircularProgressIndicator()),
                    ),
                  ),
                ),
                SafeArea(top: false, child: Column(children: [_options(), _tools()])),
              ],
            ),
          ),
        ),
      );

  Widget _canvas(Uint8List image) {
    final page = widget.page;
    final turns = page.rotation ~/ 90;
    return LayoutBuilder(
      builder: (context, constraints) {
        // Work in the image's own direction; RotatedBox turns touches to match.
        final maxW = turns.isOdd ? constraints.maxHeight : constraints.maxWidth;
        final maxH = turns.isOdd ? constraints.maxWidth : constraints.maxHeight;
        final scale = math.min(maxW / page.width, maxH / page.height);
        final box = Size(page.width * scale, page.height * scale);
        final moving = _tool == _Tool.move;
        final selected = _selected;

        return Center(
          child: RotatedBox(
            quarterTurns: turns,
            // Raw touches for drawing: a gesture only starts after some
            // movement, which would cut off dots and the start of each line.
            child: Listener(
              onPointerDown: (e) {
                if (_touching.isEmpty) _remembered = false;
                _touching.add(e.pointer);
                if (moving) {
                  _down ??= e.localPosition;
                } else if (_finger == null) {
                  _finger = e.pointer;
                  _addPoint(e.localPosition, box);
                }
              },
              onPointerMove: moving ? null : (e) => e.pointer == _finger ? _addPoint(e.localPosition, box) : null,
              onPointerUp: _lift,
              onPointerCancel: _lift,
              child: GestureDetector(
                onTapUp: moving ? (d) => setState(() => _selected = _markAt(d.localPosition, box)) : null,
                child: RawGestureDetector(
                  gestures: {
                    if (moving)
                      _MoveAndTurn: GestureRecognizerFactoryWithHandlers<_MoveAndTurn>(
                        _MoveAndTurn.new,
                        (fingers) => fingers
                          ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
                          ..onStart = ((d) => _startMove(d, box))
                          ..onUpdate = ((d) => _move(d, box))
                          ..onEnd = ((_) => _last = null),
                      ),
                  },
                  child: SizedBox.fromSize(
                    key: const ValueKey('page'),
                    size: box,
                    child: ClipRect(
                      child: CustomPaint(
                        foregroundPainter: _MarkupPainter(
                          [..._marks, if (_line != null) _drawn(_line!)],
                          selected == null ? null : _marks[selected],
                        ),
                        child: Image.memory(image, fit: BoxFit.fill, gaplessPlayback: true),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _options() {
    final selected = _selected == null ? null : _marks[_selected!];
    final markers = _tool == _Tool.highlight;
    final colors = markers ? _markers : [for (final (color, _) in inkColors) color];
    final names = markers ? _markerNames : [for (final (_, name) in inkColors) name];
    // A see-through signature stays see-through in another color.
    final current = 0xFF000000 | (selected?.color ?? (markers ? _marker : _ink));

    return SizedBox(
      height: 60,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (_tool == _Tool.move && selected == null)
            const Flexible(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  'Tap a text, signature or image to change it. With two fingers you can resize and turn it.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: Colors.white70),
                ),
              ),
            )
          else ...[
            // A picture has its own colors.
            if (selected?.type != MarkType.picture)
              for (final (i, color) in colors.indexed)
              Semantics(
                button: true,
                selected: color == current,
                label: names[i],
                child: InkResponse(
                  radius: 22,
                  onTap: () => setState(() {
                    if (selected != null) {
                      _remember();
                      _change(
                        _selected!,
                        selected.copyWith(color: selected.color & 0xFF000000 | color & 0xFFFFFF),
                      );
                    }
                    markers ? _marker = color : _ink = color;
                  }),
                  child: SizedBox(
                    width: 38,
                    height: 44,
                    child: Center(
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: Color(color),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: color == current ? Brand.beam : Colors.white54,
                            width: color == current ? 3 : 1,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(width: 10),
            if (selected == null)
              for (final (label, size) in const [('Thin', 0.002), ('Medium', 0.004), ('Thick', 0.009)])
                Semantics(
                  button: true,
                  selected: _thickness == size,
                  label: label,
                  child: InkResponse(
                    radius: 22,
                    onTap: () => setState(() => _thickness = size),
                    child: SizedBox(
                      width: 38,
                      height: 44,
                      child: Center(
                        child: Container(
                          width: 24,
                          height: 2 + size * 1000,
                          decoration: BoxDecoration(
                            color: _thickness == size ? Brand.beam : Colors.white54,
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                      ),
                    ),
                  ),
                )
            else ...[
              if (selected.type == MarkType.text) _action(Icons.edit_outlined, 'Edit text', _editText),
              _action(Icons.remove, 'Smaller', () => _resize(1 / 1.2)),
              _action(Icons.add, 'Larger', () => _resize(1.2)),
              _action(Icons.delete_outline, 'Delete', _deleteSelected),
            ],
          ],
        ],
      ),
    );
  }

  Widget _action(IconData icon, String label, VoidCallback onPressed) =>
      IconButton(onPressed: onPressed, icon: Icon(icon), tooltip: label, visualDensity: VisualDensity.compact);

  Widget _tools() {
    void use(_Tool tool) => setState(() {
          _tool = tool;
          _selected = null;
        });
    final fullAccess = context.watch<MembershipStore>().hasFullAccess;
    return Row(
      children: [
        for (final (icon, label, active, action) in [
          (Icons.open_with, 'Move', _tool == _Tool.move, () => use(_Tool.move)),
          (Icons.edit, 'Pen', _tool == _Tool.pen, () => use(_Tool.pen)),
          (Icons.border_color, 'Highlight', _tool == _Tool.highlight, () => use(_Tool.highlight)),
          (Icons.title, 'Text', false, _addText),
          (Icons.draw_outlined, 'Signature', false, _addSignature),
          (Icons.add_photo_alternate_outlined, 'Image', false, _addImage),
        ])
          Expanded(
            child: InkWell(
              onTap: action,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Icon(icon, color: active ? Brand.beam : Colors.white),
                        if (action == _addImage && !fullAccess)
                          const Positioned(top: -5, right: -8, child: PremiumLock()),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(label, style: TextStyle(fontSize: 11, color: active ? Brand.beam : Colors.white)),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Moves with one finger, and resizes and turns with two. Flutter only notices
/// two fingers when they move apart or sideways, which they hardly do to turn
/// something. Here they count from the moment both are down.
class _MoveAndTurn extends ScaleGestureRecognizer {
  @override
  void handleEvent(PointerEvent event) {
    super.handleEvent(event);
    if (event is PointerDownEvent && pointerCount > 1) resolve(GestureDisposition.accepted);
  }
}

class _MarkupPainter extends CustomPainter {
  _MarkupPainter(this.marks, this.selected);

  final List<Mark> marks;
  final Mark? selected;

  @override
  void paint(Canvas canvas, Size size) {
    paintMarks(canvas, size, marks);
    final mark = selected;
    if (mark == null) return;
    final inside = placedSize(mark, size);
    canvas
      ..save()
      ..translate(mark.x * size.width, mark.y * size.height)
      ..rotate(mark.angle)
      ..drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset.zero, width: inside.width + 12, height: inside.height + 12),
          const Radius.circular(6),
        ),
        Paint()
          ..color = Brand.tide
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_MarkupPainter old) => true;
}
