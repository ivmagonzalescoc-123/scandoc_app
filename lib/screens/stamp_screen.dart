import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../checks.dart';
import '../models.dart';
import '../services/stamps.dart';
import '../state/documents_store.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/paper_preview.dart';

const _colors = [
  (0xFF000000, 'Black'),
  (0xFF6B7280, 'Gray'),
  (0xFFB91C1C, 'Red'),
  (0xFF1D4ED8, 'Blue'),
  (0xFF15803D, 'Green'),
];

const _ideas = ['COPY', 'CONFIDENTIAL', 'DRAFT', 'FOR ID VERIFICATION ONLY'];

/// Someone's own watermark and page numbers for whole documents, with a page
/// that shows how they will look. Gives back whether they were saved.
class StampScreen extends StatefulWidget {
  const StampScreen({super.key, required this.docIds, this.page = 0});

  /// None of them is empty or locked now. They all get the same.
  final List<String> docIds;

  /// The page of the first document to show, counted from 0.
  final int page;

  @override
  State<StampScreen> createState() => _StampScreenState();
}

class _StampScreenState extends State<StampScreen> {
  /// Starts with what the documents have already, if any of them has something.
  late final Stamps _before = _docs().map((d) => d.stamps).where((s) => !s.isNone).firstOrNull ?? const Stamps();

  // Kept while they are switched off, so nothing has to be chosen again.
  late OwnWatermark _mark = _before.watermark ?? const OwnWatermark(text: 'COPY');
  late PageNumbers _numbers = _before.numbers ?? const PageNumbers();
  late bool _markOn = _before.watermark != null, _numbersOn = _before.numbers != null;

  late final _text = TextEditingController(text: _mark.text);
  late final _first = TextEditingController(text: '${_numbers.first}');
  bool _showNumbers = false, _changed = false;

  Iterable<ScanDocument> _docs() => widget.docIds.map(context.read<DocumentsStore>().byId).nonNulls;

  @override
  void initState() {
    super.initState();
    // Someone who comes here without any wants to add one.
    if (_before.isNone) _markOn = _changed = true;
  }

  @override
  void dispose() {
    _text.dispose();
    _first.dispose();
    super.dispose();
  }

  bool get _hasText => _mark.text.trim().isNotEmpty;

  Stamps get _stamps => Stamps(
        watermark: _markOn && _hasText ? _mark.copyWith(text: _mark.text.trim()) : null,
        numbers: _numbersOn ? _numbers : null,
      );

  /// Words that fill the page have to be small to be read more than once.
  StampLook _sizedFor(WatermarkAmount amount) {
    const large = 110.0, small = 36.0;
    final fills = amount == WatermarkAmount.everywhere, size = _mark.look.size;
    if (fills && size > small) return _mark.look.copyWith(size: small);
    final wasMadeSmall = _mark.amount == WatermarkAmount.everywhere && size == small;
    return !fills && wasMadeSmall ? _mark.look.copyWith(size: large) : _mark.look;
  }

  void _change(VoidCallback change) => setState(() {
        change();
        _changed = true;
      });

  Future<void> _save() async {
    final navigator = Navigator.of(context);
    try {
      await context.read<DocumentsStore>().setStamps({for (final id in widget.docIds) id: _stamps});
      navigator.pop(true);
    } catch (e) {
      if (mounted) showMessage(context, 'Could not save this', '$e');
    }
  }

  Future<void> _leave() async {
    final navigator = Navigator.of(context);
    final leave = await confirm(
      context,
      title: 'Leave without saving?',
      body: 'The watermark and page numbers stay as they were.',
      action: 'Leave',
      cancel: 'Stay',
      destructive: true,
    );
    if (leave) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final doc = context.watch<DocumentsStore>().byId(widget.docIds.first);
    if (doc == null || doc.pages.isEmpty) {
      return AppScaffold(appBar: AppBar(), body: const Center(child: Text('This document no longer exists.')));
    }
    final ready = !_markOn || _hasText;
    final several = widget.docIds.length > 1;
    return PopScope(
      canPop: !_changed,
      onPopInvokedWithResult: (left, _) {
        if (!left) _leave();
      },
      child: AppScaffold(
        appBar: AppBar(
          title: Text(several ? 'For ${widget.docIds.length} documents' : 'Watermark'),
          actions: [
            TextButton(onPressed: ready ? _save : null, child: const Text('Save')),
            const SizedBox(width: 8),
          ],
        ),
        body: LayoutBuilder(
          builder: (context, box) => Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: PaperPreview.of(
                  doc,
                  math.min(widget.page, doc.pages.length - 1),
                  // Smaller while the keyboard is open.
                  maxHeight: (box.maxHeight * 0.42).clamp(90.0, 420.0),
                  width: box.maxWidth - 32,
                  stamps: _stamps,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: false, label: Text('Watermark')),
                      ButtonSegment(value: true, label: Text('Page numbers')),
                    ],
                    selected: {_showNumbers},
                    onSelectionChanged: (v) => setState(() => _showNumbers = v.single),
                  ),
                ),
              ),
              Expanded(
                child: ListView(
                  key: ValueKey(_showNumbers),
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 24 + MediaQuery.paddingOf(context).bottom),
                  children: _showNumbers ? _numberChoices(doc) : _markChoices(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _markChoices() => [
        SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: const Text('Show a watermark'),
          subtitle: const Text('Your own words over every page'),
          value: _markOn,
          onChanged: (on) => _change(() => _markOn = on),
        ),
        if (_markOn) ...[
          const SizedBox(height: 8),
          TextField(
            controller: _text,
            maxLength: OwnWatermark.maxLength,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [FilteringTextInputFormatter.allow(stampCharacters)],
            decoration: InputDecoration(
              labelText: 'Words',
              errorText: _hasText ? null : 'Type at least one word, or turn the watermark off.',
            ),
            onChanged: (text) => _change(() => _mark = _mark.copyWith(text: text)),
          ),
          Wrap(
            spacing: 8,
            children: [
              for (final idea in _ideas)
                ActionChip(
                  label: Text(idea),
                  onPressed: () => _change(() {
                    _text.text = idea;
                    _mark = _mark.copyWith(text: idea);
                  }),
                ),
            ],
          ),
          _Choice(
            'Direction',
            values: WatermarkDirection.values,
            label: (d) => d.label,
            selected: _mark.direction,
            onSelected: (d) => _change(() => _mark = _mark.copyWith(direction: d)),
          ),
          _Choice(
            'How many',
            values: WatermarkAmount.values,
            label: (a) => a.label,
            selected: _mark.amount,
            onSelected: (a) => _change(() => _mark = _mark.copyWith(amount: a, look: _sizedFor(a))),
          ),
          _LookChoices(
            _mark.look,
            sizes: (10, 150),
            onChanged: (look) => _change(() => _mark = _mark.copyWith(look: look)),
          ),
        ],
      ];

  List<Widget> _numberChoices(ScanDocument doc) {
    final last = _numbers.first + doc.pages.length - 1;
    return [
      SwitchListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
        title: const Text('Show page numbers'),
        value: _numbersOn,
        onChanged: (on) => _change(() => _numbersOn = on),
      ),
      if (_numbersOn) ...[
        _Choice(
          'Style',
          values: NumberStyle.values,
          label: (s) => s.write(_numbers.first, last),
          selected: _numbers.style,
          onSelected: (s) => _change(() => _numbers = _numbers.copyWith(style: s)),
        ),
        _Choice(
          'Place',
          values: NumberPlace.values,
          label: (p) => p.label,
          selected: _numbers.place,
          onSelected: (p) => _change(() => _numbers = _numbers.copyWith(place: p)),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _first,
          keyboardType: TextInputType.number,
          inputFormatters: digitsOnly(4),
          decoration: const InputDecoration(labelText: 'Number of the first page'),
          onChanged: (text) => _change(() => _numbers = _numbers.copyWith(first: int.tryParse(text) ?? 1)),
        ),
        if (_markOn)
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            title: const Text('Same look as the watermark'),
            subtitle: const Text('Its font, color and opacity'),
            value: _numbers.likeWatermark,
            onChanged: (on) => _change(() => _numbers = _numbers.copyWith(likeWatermark: on)),
          ),
        _LookChoices(
          _numbers.look,
          sizes: (8, 36),
          onlySize: _markOn && _numbers.likeWatermark,
          onChanged: (look) => _change(() => _numbers = _numbers.copyWith(look: look)),
        ),
      ],
    ];
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
      );
}

/// A few things to choose one of.
class _Choice<T> extends StatelessWidget {
  const _Choice(
    this.title, {
    required this.values,
    required this.label,
    required this.selected,
    required this.onSelected,
    this.family,
  });

  final String title;
  final List<T> values;
  final String Function(T value) label;

  /// Shows a choice in its own letters.
  final String Function(T value)? family;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Label(title),
          Wrap(
            spacing: 8,
            children: [
              for (final value in values)
                ChoiceChip(
                  showCheckmark: false,
                  label: Text(
                    label(value),
                    style: family == null ? null : TextStyle(fontFamily: family!(value), fontWeight: FontWeight.w400),
                  ),
                  selected: value == selected,
                  onSelected: (_) => onSelected(value),
                ),
            ],
          ),
        ],
      );
}

/// Font, size, opacity and color.
class _LookChoices extends StatelessWidget {
  const _LookChoices(this.look, {required this.sizes, required this.onChanged, this.onlySize = false});

  final StampLook look;

  /// The smallest and largest letters.
  final (double, double) sizes;
  final bool onlySize;
  final ValueChanged<StampLook> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!onlySize)
          _Choice(
            'Font',
            values: StampFont.values,
            label: (f) => f.label,
            family: (f) => f.family,
            selected: look.font,
            onSelected: (f) => onChanged(look.copyWith(font: f)),
          ),
        _slider(
          'Font size',
          '${look.size.round()}',
          value: look.size,
          min: sizes.$1,
          max: sizes.$2,
          onChanged: (v) => onChanged(look.copyWith(size: v.roundToDouble())),
        ),
        if (!onlySize) ...[
          _slider(
            'Opacity',
            '${look.opacity}%',
            value: look.opacity.toDouble(),
            min: 5,
            max: 100,
            onChanged: (v) => onChanged(look.copyWith(opacity: v.round())),
          ),
          const _Label('Color'),
          Wrap(
            children: [
              for (final (color, name) in _colors)
                Semantics(
                  button: true,
                  selected: look.color == color,
                  label: name,
                  child: InkWell(
                    onTap: () => onChanged(look.copyWith(color: color)),
                    customBorder: const CircleBorder(),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: Color(color),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: look.color == color ? scheme.primary : GlassStyle.of(context).edge,
                            width: look.color == color ? 3 : 1,
                          ),
                        ),
                        child: look.color == color ? const Icon(Icons.check, size: 18, color: Colors.white) : null,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _slider(
    String title,
    String shown, {
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
  }) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: _Label(title)),
              Padding(padding: const EdgeInsets.fromLTRB(4, 16, 4, 4), child: Text(shown)),
            ],
          ),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            semanticFormatterCallback: (v) => '$title ${v.round()}',
            onChanged: onChanged,
          ),
        ],
      );
}
