import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:provider/provider.dart';

import '../services/id_photo.dart';
import '../state/documents_store.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';

const _backgrounds = [
  (Color(0xFFFFFFFF), 'White'),
  (Color(0xFF9CC9F5), 'Light blue'),
  (Color(0xFF1E4FA3), 'Blue'),
  (Color(0xFFC62828), 'Red'),
];

/// Turns one photo of a person into a sheet of ID photos to print. Pops with
/// the ID of the new document.
class IdPhotoScreen extends StatefulWidget {
  const IdPhotoScreen({super.key, required this.photo});

  /// This screen disposes of it.
  final ui.Image photo;

  @override
  State<IdPhotoScreen> createState() => _IdPhotoScreenState();
}

class _IdPhotoScreenState extends State<IdPhotoScreen> {
  var _view = TransformationController();

  PhotoSize _size = PhotoSize.twoInch;
  PhotoPaper _paper = PhotoPaper.photo;
  int? _copies;

  /// Null keeps the photo as it is.
  Color? _background;
  ui.Image? _person;

  /// The frame the photo was last placed in, to place it again when it changes.
  Size? _frame;

  int get _most => mostCopies(_size, _paper);
  int get _count => math.min(_copies ?? _most, _most);
  ui.Image get _shown => _background == null ? widget.photo : _person!;

  @override
  void dispose() {
    _view.dispose();
    widget.photo.dispose();
    _person?.dispose();
    super.dispose();
  }

  /// The photo's size when it just covers the frame.
  Size _cover(Size frame) {
    final scale = math.max(frame.width / widget.photo.width, frame.height / widget.photo.height);
    return Size(widget.photo.width * scale, widget.photo.height * scale);
  }

  /// Starts in the middle, and near the top because that is where faces are.
  void _place(Size frame) {
    if (_frame == frame) return;
    _frame = frame;
    final photo = _cover(frame), old = _view;
    _view = TransformationController(
      Matrix4.translationValues(-(photo.width - frame.width) / 2, -(photo.height - frame.height) * 0.2, 0),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  /// The part of the photo in the frame, from 0 to 1.
  Rect get _crop {
    final frame = _frame!, photo = _cover(frame);
    final from = _view.toScene(Offset.zero), to = _view.toScene(frame.bottomRight(Offset.zero));
    double part(double at, double length) => (at / length).clamp(0.0, 1.0);
    return Rect.fromLTRB(
      part(from.dx, photo.width),
      part(from.dy, photo.height),
      part(to.dx, photo.width),
      part(to.dy, photo.height),
    );
  }

  Future<void> _chooseBackground(Color? color) async {
    if (color != null && _person == null) {
      try {
        final person = await withProgress(context, 'Finding the person…', () => cutOutPerson(widget.photo));
        if (!mounted) return person?.dispose();
        if (person == null) {
          return showMessage(context, 'Nobody was found in this photo',
              'Use a photo of one person from the chest up, in good light. You can still keep the background as it is.');
        }
        _person = person;
      } catch (e) {
        if (mounted) showMessage(context, 'Could not change the background', '$e');
        return;
      }
    }
    setState(() => _background = color);
  }

  Future<void> _make() async {
    final store = context.read<DocumentsStore>(), navigator = Navigator.of(context);
    final sheet = layoutPhotos(_size, _paper, _count)!;
    try {
      final doc = await withProgress(context, 'Making the sheet…', () async {
        final jpeg = await photoSheet(_shown, _crop, sheet, _background);
        return store.createFromPhotoSheet(jpeg, _paper.size);
      });
      navigator.pop(doc.id);
    } catch (e) {
      if (mounted) showMessage(context, 'Could not make the sheet', '$e');
    }
  }

  Future<void> _saveOne() async {
    try {
      final saved = await withProgress(context, 'Saving the photo…', () async {
        if (!await Gal.requestPermission()) return false;
        await Gal.putImageBytes(await singlePhoto(_shown, _crop, _size, _background), name: 'ID photo');
        return true;
      });
      if (!mounted) return;
      if (!saved) {
        return showMessage(
            context, 'Photo access needed', 'Allow ScanDoc to add photos in your phone’s Settings, then try again.');
      }
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Photo saved to your gallery')));
    } catch (e) {
      if (mounted) showMessage(context, 'Could not save the photo', '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final screen = MediaQuery.sizeOf(context);
    final height = math.min(screen.height * 0.36, (screen.width - 80) / _size.aspect);
    final frame = Size(height * _size.aspect, height);
    _place(frame);
    final photo = _cover(frame);

    return AppScaffold(
      appBar: AppBar(title: const Text('ID photo')),
      // The photo stays above the list, or dragging it would scroll the page.
      body: Column(
        children: [
          const SizedBox(height: 8),
          Center(
            child: Container(
              width: frame.width,
              height: frame.height,
              clipBehavior: Clip.antiAlias,
              foregroundDecoration: BoxDecoration(border: Border.all(color: Theme.of(context).colorScheme.primary)),
              decoration: BoxDecoration(color: _background ?? Colors.white),
              child: Stack(
                children: [
                  InteractiveViewer(
                    transformationController: _view,
                    constrained: false,
                    minScale: 1,
                    maxScale: 6,
                    child: SizedBox.fromSize(
                      size: photo,
                      child: RawImage(image: _shown, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
                    ),
                  ),
                  const Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _FacePainter()))),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Drag and pinch the photo until the head fills the oval.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: muted),
          ),
          const SizedBox(height: 4),
          Expanded(child: _choices(context, muted)),
        ],
      ),
    );
  }

  Widget _choices(BuildContext context, Color muted) => ListView(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          _label('Size'),
          _chips(PhotoSize.values, _size, (s) => s.label, (s) => setState(() {
                _size = s;
                _copies = null;
              })),
          _label('Background'),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                showCheckmark: false,
                label: const Text('As it is'),
                selected: _background == null,
                onSelected: (_) => _chooseBackground(null),
              ),
              for (final (color, name) in _backgrounds)
                ChoiceChip(
                  showCheckmark: false,
                  avatar: DecoratedBox(
                    decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: Colors.black26)),
                    child: const SizedBox.square(dimension: 18),
                  ),
                  label: Text(name),
                  selected: _background == color,
                  onSelected: (_) => _chooseBackground(color),
                ),
            ],
          ),
          _label('Paper'),
          _chips(PhotoPaper.values, _paper, (p) => p.label, (p) => setState(() {
                _paper = p;
                _copies = null;
              })),
          Row(
            children: [
              Expanded(child: _label(_size == PhotoSize.both ? 'Sets' : 'Copies')),
              IconButton(
                onPressed: _count > 1 ? () => setState(() => _copies = _count - 1) : null,
                icon: const Icon(Icons.remove_circle_outline),
                tooltip: 'Fewer',
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 28),
                child: Text('$_count', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
              ),
              IconButton(
                onPressed: _count < _most ? () => setState(() => _copies = _count + 1) : null,
                icon: const Icon(Icons.add_circle_outline),
                tooltip: 'More',
              ),
            ],
          ),
          if (_size == PhotoSize.both)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                'Each set has two 2 × 2 and four 1 × 1 photos.',
                style: TextStyle(fontSize: 13, color: muted),
              ),
            ),
          const SizedBox(height: 16),
          FilledButton.icon(onPressed: _make, icon: const Icon(Icons.grid_view), label: const Text('Make the sheet')),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _saveOne,
            icon: const Icon(Icons.download),
            label: const Text('Save one photo'),
          ),
          const SizedBox(height: 12),
          Text(
            'Print the sheet at its actual size (100%), not “fit to page”, or the photos get the wrong size.',
            style: TextStyle(fontSize: 13, color: muted),
          ),
        ],
      );

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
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

/// Where the head should be: a bit above the middle, two thirds of the height.
class _FacePainter extends CustomPainter {
  const _FacePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final height = size.height * 0.62;
    final oval = Rect.fromCenter(
      center: Offset(size.width / 2, size.height * 0.45),
      width: height * 0.74,
      height: height,
    );
    for (final (width, color) in const [(3.5, Color(0x66000000)), (1.8, Brand.beam)]) {
      canvas.drawOval(
        oval,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_FacePainter old) => false;
}
