import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../services/attire.dart';
import '../services/id_photo.dart';
import '../services/marks.dart';
import '../services/pixels.dart';
import '../state/documents_store.dart';
import '../state/id_photo_store.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/id_photo_actions.dart' show saveIdPhoto;
import '../widgets/segments.dart';
import 'cut_out_screen.dart';
import 'signature_screen.dart';

const _white = Color(0xFFFFFFFF);
const _backgrounds = [
  (_white, 'White'),
  (Color(0xFF9CC9F5), 'Sky blue'),
  (Color(0xFF1E4FA3), 'Blue'),
  (Color(0xFFC62828), 'Red'),
];

enum _Step {
  clothes('Clothes', Icons.checkroom),
  background('Background', Icons.wallpaper),
  size('Size', Icons.crop_portrait),
  name('Name tag', Icons.badge_outlined);

  const _Step(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// Turns one photo of a person into ID photos: other clothes, another
/// background, a size and a name tag. All of it shows at once, and stays in
/// ScanDoc by itself. Pops with the ID of the new document if a sheet was made.
class IdPhotoScreen extends StatefulWidget {
  const IdPhotoScreen({super.key, required this.portrait, this.kept, this.clothes});

  /// This screen disposes of it.
  final Portrait portrait;

  /// The photo to go on with. Null for a new one.
  final KeptIdPhoto? kept;

  /// What the person on it wears, if that isn't their own. This screen disposes of
  /// it too.
  final AttirePictures? clothes;

  @override
  State<IdPhotoScreen> createState() => _IdPhotoScreenState();
}

class _IdPhotoScreenState extends State<IdPhotoScreen> {
  _Step _step = _Step.clothes;
  PhotoSize _size = PhotoSize.twoInch;
  PhotoPaper _paper = PhotoPaper.photo;
  int? _copies;

  Color? _background;
  Attire? _attire;

  /// The suit to start with, or the one that was worn last.
  Attire _suit = Attire.values.first;

  /// What was tapped last. Clothes take a moment to open.
  Attire? _wanted;
  final Map<Attire, AttirePictures> _clothes = {};

  /// How someone dragged and pinched the clothes. Null while they fit by themselves.
  ClothesFit? _fitted;
  ClothesFit get _fit => _fitted ?? fitFor(widget.portrait.body);

  TagKind _tag = TagKind.none;
  final _name = TextEditingController();
  Signature? _signature;

  late PhotoView _view = startView(_size, _look, widget.portrait);

  /// Whether someone moved the photo, which is then left where it is.
  bool _moved = false;
  PhotoView? _from;
  Offset _touch = Offset.zero;

  /// How the clothes were when a finger touched them. Null when it touched the
  /// photo above them.
  ClothesFit? _fitFrom;

  late final IdPhotoKeeper _keeper;
  bool _leaving = false;

  int get _most => mostCopies(_size, _paper);
  int get _count => math.min(_copies ?? _most, _most);

  PhotoLook get _look => PhotoLook(
        background: _background,
        attire: _attire,
        pictures: _clothes[_attire],
        fit: _fit,
        tag: switch (_tag) {
          TagKind.none => null,
          TagKind.filled => NameTag(name: _name.text.trim(), signature: _signature),
          TagKind.empty => const NameTag(),
        },
      );

  @override
  void initState() {
    super.initState();
    // First, because it looks at what is there before anything changes.
    _keeper = context.read<DocumentsStore>().idPhotos.keep(widget.portrait, widget.kept);
    if (widget.kept?.plan case final plan?) _goOn(plan);
    if (widget.portrait.person != null) return;
    // Nothing is lost, also if someone leaves right away or the phone stops ScanDoc.
    _keep().ignore();
    // Starts at once, while people look at the first choices.
    widget.portrait.cutOut().then((found) {
      if (!mounted || !found) return;
      setState(() {
        _background ??= _white;
        _show();
      });
      _keeper.pictures().ignore();
    }, onError: (_) {}); // Says so when someone chooses what needs it.
  }

  /// Shows a kept photo as it was left.
  void _goOn(PhotoPlan plan) {
    _size = plan.size;
    _background = plan.background;
    _fitted = plan.fit;
    _tag = plan.tag;
    _name.text = plan.name;
    _signature = plan.signature;
    if ((plan.attire, widget.clothes) case (final attire?, final clothes?)) {
      _clothes[attire] = clothes;
      _attire = _wanted = _suit = attire;
    }
    if (plan.view case final view?) {
      _moved = true;
      _view = limitView(view, _size, _look, widget.portrait);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    for (final pictures in _clothes.values) {
      pictures.front.dispose();
      pictures.behind?.dispose();
    }
    widget.portrait.dispose();
    super.dispose();
  }

  /// After another size or other clothes: shows the whole head again, or goes on
  /// with how someone placed it.
  void _show() =>
      _view = _moved ? limitView(_view, _size, _look, widget.portrait) : startView(_size, _look, widget.portrait);

  PhotoPlan get _plan => PhotoPlan(
        size: _size,
        background: _background,
        attire: _attire,
        fit: _fitted,
        tag: _tag,
        name: _name.text.trim(),
        signature: _signature,
        view: _moved ? _view : null,
      );

  /// Makes the file as the photo is now, whatever is changed in the meantime.
  Future<Uint8List> Function(PhotoFormat format) get _make {
    final portrait = widget.portrait, look = _look, view = _view, size = _size.single;
    return (format) => singlePhoto(
          size,
          (canvas, place) => paintIdPhoto(canvas, place, portrait, look, view),
          format: format,
        );
  }

  /// Keeps the photo and all choices in ScanDoc, under "ID photos".
  Future<void> _keep() => _keeper.finish(_plan, _make);

  /// Everything large is written by then, so this hardly takes any time.
  Future<void> _leave() async {
    if (_leaving) return;
    setState(() => _leaving = true);
    final navigator = Navigator.of(context), messenger = ScaffoldMessenger.of(context);
    try {
      await _keep();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Your last changes could not be kept. $e')));
    }
    if (mounted) navigator.pop();
  }

  void _paint(Canvas canvas, Rect place) => paintIdPhoto(canvas, place, widget.portrait, _look, _view);

  /// Whether the person was found, which other clothes and backgrounds need. For
  /// clothes also their [head] alone.
  Future<bool> _found({bool head = false}) async {
    final portrait = widget.portrait;
    if ((head ? portrait.bare : portrait.person) != null) return true;
    try {
      final found = await withProgress(
        context,
        portrait.person == null ? 'Finding the person…' : 'Taking your clothes off the photo…',
        head ? portrait.takeHead : portrait.cutOut,
      );
      _keeper.pictures().ignore();
      if (found || !mounted) return found;
      showMessage(context, 'Nobody was found in this photo',
          'Use a photo of one person from the chest up, in good light. You can still keep the photo as it is.');
    } catch (e) {
      if (mounted) showMessage(context, 'Could not find the person', '$e');
    }
    return false;
  }

  Future<void> _wear(Attire? attire) async {
    _wanted = attire;
    if (attire != null) {
      if (!await _found(head: true)) return;
      if (_clothes[attire] == null) {
        final pictures = await attire.open();
        // Tapped twice while it was opening.
        if (!mounted || _clothes[attire] != null) {
          pictures.front.dispose();
          pictures.behind?.dispose();
        } else {
          _clothes[attire] = pictures;
        }
      }
    }
    // Something else was chosen in the meantime.
    if (!mounted || _wanted != attire) return;
    setState(() {
      _attire = attire;
      _suit = attire ?? _suit;
      if (attire != null) _background ??= _white;
      _show();
    });
  }

  Future<void> _color(Color? color) async {
    if (color != null && !await _found() || !mounted) return;
    setState(() {
      _background = color;
      // The old clothes are part of what is behind.
      if (color == null) _attire = _wanted = null;
      _show();
    });
  }

  void _setFit(ClothesFit? fit) => setState(() {
        _fitted = fit == null ? null : limitFit(fit);
        _view = limitView(_view, _size, _look, widget.portrait);
      });

  /// Lets people erase and bring back parts of the person themselves.
  Future<void> _cutByHand() async {
    final dressed = _attire != null;
    if (!await _found(head: dressed) || !mounted) return;
    final image = await openPage<ui.Image>(context, CutOutScreen(portrait: widget.portrait, look: _look));
    if (image == null) return;
    if (!mounted) return image.dispose();
    setState(() {
      _background ??= _white;
      widget.portrait.correct(image, bare: dressed);
    });
    _keeper.pictures().ignore();
  }

  // ------------------------------------------------------------------ Name tag

  Future<void> _sign() async {
    final storage = context.read<DocumentsStore>().storage;
    final saved = await storage.loadSignatures();
    if (!mounted) return;
    var draw = saved.isEmpty;
    if (!draw) {
      final chosen = await showGlassSheet<int>(
        context,
        title: 'Signature',
        builder: (sheet) => [
          for (final (i, signature) in saved.indexed)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Semantics(
                button: true,
                label: 'Use signature ${i + 1}',
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => Navigator.pop(sheet, i),
                  child: Ink(
                    height: 84,
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                    child: CustomPaint(painter: SignaturePreview(signature)),
                  ),
                ),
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
      );
      if (chosen == null || !mounted) return;
      draw = chosen < 0;
      if (!draw) setState(() => _signature = saved[chosen]);
    }
    if (!draw) return;
    final result = await Navigator.of(context).push(
      MaterialPageRoute<NewSignature>(fullscreenDialog: true, builder: (_) => const SignatureScreen()),
    );
    if (result == null || !mounted) return;
    setState(() => _signature = result.signature);
    if (result.save) await storage.saveSignatures([result.signature, ...saved]);
  }

  // -------------------------------------------------------------------- Saving

  Future<void> _save() async {
    // It is kept as it is saved, also when someone goes on changing it.
    _keep().ignore();
    await saveIdPhoto(
      context,
      isSeeThrough: _look.isSeeThrough,
      make: _make,
      note: _size.isSet ? 'This is only the 2 × 2 photo. “Print sheet” makes the whole set.' : '',
    );
  }

  Future<void> _print() async {
    final go = await showGlassSheet<bool>(
      context,
      title: 'Print a sheet',
      builder: (_) => [StatefulBuilder(builder: (sheet, refresh) => _paperChoices(sheet, refresh))],
    );
    if (go != true || !mounted) return;
    final store = context.read<DocumentsStore>(), navigator = Navigator.of(context);
    final sheet = layoutPhotos(_size, _paper, _count)!;
    try {
      final doc = await withProgress(context, 'Making the sheet…', () async {
        await _keep();
        return store.createFromPhotoSheet(await photoSheet(sheet, _paint), _paper.size);
      });
      navigator.pop(doc.id);
    } catch (e) {
      if (mounted) showMessage(context, 'Could not make the sheet', '$e');
    }
  }

  Widget _paperChoices(BuildContext sheet, StateSetter refresh) {
    final layout = layoutPhotos(_size, _paper, _count)!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: math.min(220, MediaQuery.sizeOf(sheet).height * 0.3),
            child: Center(
              child: AspectRatio(
                aspectRatio: layout.paper.aspectRatio,
                child: DecoratedBox(
                  decoration: const BoxDecoration(boxShadow: [BoxShadow(color: Color(0x330B1E4A), blurRadius: 10)]),
                  child: RepaintBoundary(child: CustomPaint(painter: _SheetPainter(layout, _paint))),
                ),
              ),
            ),
          ),
          _label('Paper'),
          _chips(PhotoPaper.values, _paper, (p) => p.label, (p) => refresh(() {
                _paper = p;
                _copies = null;
              })),
          Row(
            children: [
              Expanded(child: _label(_size.isSet ? 'Sets' : 'Copies')),
              IconButton(
                onPressed: _count > 1 ? () => refresh(() => _copies = _count - 1) : null,
                icon: const Icon(Icons.remove_circle_outline),
                tooltip: 'Fewer',
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 28),
                child: Text('$_count', textAlign: TextAlign.center, style: Theme.of(sheet).textTheme.titleMedium),
              ),
              IconButton(
                onPressed: _count < _most ? () => refresh(() => _copies = _count + 1) : null,
                icon: const Icon(Icons.add_circle_outline),
                tooltip: 'More',
              ),
            ],
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: () => Navigator.pop(sheet, true),
            icon: const Icon(Icons.grid_view),
            label: const Text('Make the sheet'),
          ),
          const SizedBox(height: 8),
          Text(
            'Print it at its actual size (100%), not “fit to page”, or the photos get the wrong size.',
            style: TextStyle(fontSize: 13, color: Theme.of(sheet).colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------------- Screen

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final screen = MediaQuery.sizeOf(context);
    final height = math.min(screen.height * 0.38, (screen.width - 80) / _size.aspect);
    final frame = Size(height * _size.aspect, height);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (left, _) => left ? null : _leave(),
      child: AbsorbPointer(absorbing: _leaving, child: _page(muted, frame)),
    );
  }

  Widget _page(Color muted, Size frame) {
    return AppScaffold(
      appBar: AppBar(
        title: const Text('ID photo'),
        actions: [
          if (_leaving)
            const Padding(
              padding: EdgeInsets.only(right: 20),
              child: SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2.5, semanticsLabel: 'Keeping your photo'),
              ),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            const SizedBox(height: 8),
            // Above the list, or dragging the photo would scroll the page.
            Center(
              child: GestureDetector(
                key: const ValueKey('photo'),
                onScaleStart: (d) => _touchPhoto(d.localFocalPoint, frame),
                onScaleUpdate: (d) => _drag(d, frame),
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(border: Border.all(color: Brand.line)),
                  child: RepaintBoundary(child: CustomPaint(size: frame, painter: _PhotoPainter(_paint, checkered: _look.isSeeThrough))),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                _attire == null
                    ? 'Drag and pinch the photo to place it.'
                    : 'Drag and pinch the clothes, or the face.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: muted),
              ),
            ),
            _steps(context),
            Expanded(
              child: ListView(
                key: ValueKey(_step),
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                children: switch (_step) {
                  _Step.clothes => _clothesChoices(muted),
                  _Step.background => _backgroundChoices(muted),
                  _Step.size => _sizeChoices(muted),
                  _Step.name => _nameChoices(muted),
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _save,
                      child: const FittedBox(fit: BoxFit.scaleDown, child: Text('Save photo')),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _print,
                      child: const FittedBox(fit: BoxFit.scaleDown, child: Text('Print sheet')),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The place on the photo below a finger, in heads from the chin.
  Offset _under(Offset at, Size frame, PhotoView view) {
    final room = _look.room(frame);
    return Offset(view.x, view.y) + (at - room.center(Offset.zero)) * (view.high / room.height);
  }

  void _touchPhoto(Offset at, Size frame) {
    _from = _view;
    _touch = at;
    _fitFrom = _attire != null && _under(at, frame, _view).dy > 0.04 ? _fit : null;
  }

  void _drag(ScaleUpdateDetails d, Size frame) {
    final from = _from;
    if (from == null) return;
    if (_fitFrom case final fit?) {
      // The place on the clothes below the fingers stays below them.
      final now = _under(d.localFocalPoint, frame, _view);
      final size = limitFit((size: fit.size * d.scale, wide: fit.wide, x: 0, y: 0)).size;
      final spot = (_under(_touch, frame, from) - Offset(fit.x, fit.y)) / fit.size;
      return _setFit((size: size, wide: fit.wide, x: now.dx - spot.dx * size, y: now.dy - spot.dy * size));
    }
    final room = _look.room(frame), high = from.high / d.scale;
    // The place below the fingers stays below them.
    final before = (_touch - room.center(Offset.zero)) * (from.high / room.height);
    final now = (d.localFocalPoint - room.center(Offset.zero)) * (high / room.height);
    setState(() {
      _moved = true;
      _view = limitView(
        (x: from.x + before.dx - now.dx, y: from.y + before.dy - now.dy, high: high),
        _size,
        _look,
        widget.portrait,
      );
    });
  }

  Widget _steps(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
      child: Row(
        children: [
          for (final step in _Step.values)
            Expanded(
              child: Semantics(
                button: true,
                selected: step == _step,
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => setState(() => _step = step),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      children: [
                        Icon(step.icon, color: step == _step ? colors.primary : colors.onSurfaceVariant),
                        const SizedBox(height: 3),
                        Text(
                          step.label,
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: step == _step ? FontWeight.w700 : FontWeight.w500,
                            color: step == _step ? colors.primary : colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _clothesChoices(Color muted) => [
        Segments<bool>(
          choices: const {false: 'My own clothes', true: 'Digital suit'},
          selected: _attire != null,
          onChanged: (suit) => _wear(suit ? _suit : null),
        ),
        const SizedBox(height: 14),
        if (_attire != null) ...[
          SizedBox(
            height: 112,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final attire in Attire.values)
                  _AttireCard(
                    label: attire.label,
                    asset: attire.asset,
                    selected: _attire == attire,
                    onTap: () => _wear(attire),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: LabeledSlider(
                  'Size',
                  value: _fit.size,
                  min: 0.5,
                  max: 1.5,
                  onChanged: (v) => _setFit((size: v, wide: _fit.wide, x: _fit.x, y: _fit.y)),
                ),
              ),
              Expanded(
                child: LabeledSlider(
                  'Shoulders',
                  value: _fit.wide,
                  min: 0.7,
                  max: 1.4,
                  onChanged: (v) => _setFit((size: _fit.size, wide: v, x: _fit.x, y: _fit.y)),
                ),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: TextButton.icon(
                  onPressed: _fitted == null ? null : () => _setFit(null),
                  icon: const Icon(Icons.auto_fix_high),
                  label: const Text('Fit it for me'),
                ),
              ),
              Expanded(child: _byHandButton()),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Some offices refuse changed clothes, such as for the Personal Data Sheet. Ask first.',
            style: TextStyle(fontSize: 13, color: muted),
          ),
        ],
      ];

  Widget _byHandButton() => TextButton.icon(
        onPressed: _cutByHand,
        icon: const Icon(Icons.content_cut),
        label: const Text('Cut out by hand'),
      );

  List<Widget> _backgroundChoices(Color muted) => [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (color, name) in <(Color?, String)>[(null, 'Original'), (seeThrough, 'None'), ..._backgrounds])
              Expanded(
                child: _Swatch(
                  name: name,
                  selected: _background == color,
                  onTap: () => _color(color),
                  paint: (canvas, place) => switch (color) {
                    null => _paintFace(canvas, place),
                    seeThrough => paintCheckered(canvas, place, side: 7),
                    _ => canvas.drawRect(place, Paint()..color = color),
                  },
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        if (_look.isSeeThrough)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
            child: Text(
              'Stays see-through as PNG, and on a page in ScanDoc. JPG, PDF and prints get white.',
              style: TextStyle(fontSize: 13, color: muted),
            ),
          ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.content_cut),
            title: const Text('Cut out by hand'),
            subtitle: const Text('Erase what is left over, or bring back what is missing'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _cutByHand,
          ),
        ),
      ];

  /// The head on the photo as it was taken.
  void _paintFace(Canvas canvas, Rect place) {
    final photo = widget.portrait.photo, head = widget.portrait.head;
    final side = math.min(head.size * 1.7, math.min(photo.width, photo.height).toDouble()), half = side / 2;
    final middle = Offset(
      head.chinX.clamp(half, photo.width - half).toDouble(),
      (head.chinY - head.size / 2).clamp(half, photo.height - half).toDouble(),
    );
    canvas.drawImageRect(photo, Rect.fromCircle(center: middle, radius: half), place, smoothly);
  }

  List<Widget> _sizeChoices(Color muted) => [
        _chips(PhotoSize.values, _size, (s) => s.label, (s) => setState(() {
              _size = s;
              _copies = null;
              _show();
            })),
        if (_size.note case final note?)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: Text(note, style: TextStyle(fontSize: 13, color: muted)),
          ),
      ];

  List<Widget> _nameChoices(Color muted) => [
        Segments<TagKind>(
          choices: const {TagKind.none: 'None', TagKind.filled: 'Fill in here', TagKind.empty: 'Write by hand'},
          selected: _tag,
          onChanged: (tag) => setState(() {
            _tag = tag;
            _show();
          }),
        ),
        if (_tag == TagKind.filled) ...[
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            maxLength: 48,
            decoration: const InputDecoration(labelText: 'Full name', hintText: 'Juan P. Dela Cruz Jr.', counterText: ''),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _sign,
            icon: const Icon(Icons.draw_outlined),
            label: Text(_signature == null ? 'Add your signature' : 'Change the signature'),
          ),
        ],
        if (_tag != TagKind.none)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
            child: Text(
              _tag == TagKind.filled
                  ? 'Some offices want both written by hand.'
                  : 'The card stays empty, to write your name and sign after printing.',
              style: TextStyle(fontSize: 13, color: muted),
            ),
          ),
      ];

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 10, 4, 4),
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
      );

  Widget _chips<T>(List<T> values, T selected, String Function(T) label, ValueChanged<T> onSelected) => Wrap(
        spacing: 8,
        children: [
          for (final value in values)
            ChoiceChip(
              showCheckmark: false,
              label: Text(label(value)),
              selected: value == selected,
              onSelected: (_) => onSelected(value),
            ),
        ],
      );
}

/// A background to choose, in a circle. A ring is around the one that is on.
class _Swatch extends StatelessWidget {
  const _Swatch({required this.name, required this.selected, required this.onTap, required this.paint});

  final String name;
  final bool selected;
  final VoidCallback onTap;
  final void Function(Canvas canvas, Rect place) paint;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          children: [
            AnimatedContainer(
              duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 180),
              width: 50,
              height: 50,
              padding: EdgeInsets.all(selected ? 4.5 : 3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: selected ? colors.primary : Colors.transparent, width: 2.5),
              ),
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: const Color(0x330B1E4A))),
                child: ClipOval(child: CustomPaint(painter: _PhotoPainter(paint, checkered: false))),
              ),
            ),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                name,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 12,
                  letterSpacing: 0,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AttireCard extends StatelessWidget {
  const _AttireCard({required this.label, required this.asset, required this.selected, required this.onTap});

  final String label, asset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: SizedBox(
          width: 88,
          child: Column(
            children: [
              Container(
                width: 78,
                height: 78,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: const Color(0xFFD9E3EE),
                  borderRadius: BorderRadius.circular(14),
                ),
                foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: selected ? colors.primary : Brand.line, width: selected ? 3 : 1),
                ),
                // The collar and the chest tell the clothes apart.
                child: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Image.asset(asset, fit: BoxFit.cover, alignment: Alignment.topCenter, cacheWidth: 260),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PhotoPainter extends CustomPainter {
  const _PhotoPainter(this.draw, {required this.checkered});

  final void Function(Canvas canvas, Rect place) draw;
  final bool checkered;

  @override
  void paint(Canvas canvas, Size size) {
    if (checkered) paintCheckered(canvas, Offset.zero & size);
    draw(canvas, Offset.zero & size);
  }

  @override
  bool shouldRepaint(_PhotoPainter old) => true;
}

class _SheetPainter extends CustomPainter {
  const _SheetPainter(this.sheet, this.draw);

  final PhotoSheet sheet;
  final void Function(Canvas canvas, Rect place) draw;

  @override
  void paint(Canvas canvas, Size size) => paintSheet(canvas, size, sheet, draw);

  @override
  bool shouldRepaint(_SheetPainter old) => true;
}
