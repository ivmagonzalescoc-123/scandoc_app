import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models.dart';
import '../services/scanner.dart';
import '../widgets/common.dart';
import '../widgets/document_actions.dart';
import '../widgets/glass.dart';
import '../widgets/paper_preview.dart';

/// The pages to add (counted from 0, per PDF) and the place in the document to
/// put them: 0 is before its first page.
typedef PagesToAdd = ({List<(PickedPdf, List<int>)> parts, int at});

enum _Place { start, after, end }

/// Chooses which pages of some PDFs to add to [doc], and where.
class AddPagesScreen extends StatefulWidget {
  const AddPagesScreen({super.key, required this.doc, required this.pdfs, this.render = renderPdf});

  final ScanDocument doc;
  final List<PickedPdf> pdfs;

  @visibleForTesting
  final Stream<Uint8List> Function(Uint8List pdf, {List<int>? pages, double dpi}) render;

  @override
  State<AddPagesScreen> createState() => _AddPagesScreenState();
}

class _Source {
  _Source(this.pdf);

  final PickedPdf pdf;
  final List<Uint8List> previews = [];
  final Set<int> skipped = {};
  bool failed = false;

  int get chosen => previews.length - skipped.length;
}

class _AddPagesScreenState extends State<AddPagesScreen> {
  late final _sources = [for (final pdf in widget.pdfs) _Source(pdf)];
  bool _loading = true;
  _Place _place = _Place.end;
  int _after = 1;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    for (final source in _sources) {
      try {
        // Small previews only; the chosen pages are rendered sharply later.
        await for (final png in widget.render(source.pdf.bytes, dpi: 36)) {
          if (!mounted) return;
          setState(() => source.previews.add(png));
        }
        source.failed = source.previews.isEmpty;
      } catch (_) {
        source.previews.clear();
        source.skipped.clear();
        source.failed = true;
      }
      if (!mounted) return;
    }
    setState(() => _loading = false);
  }

  int get _count => _sources.fold(0, (sum, s) => sum + s.chosen);

  void _done() => Navigator.pop<PagesToAdd>(context, (
        parts: [
          for (final s in _sources)
            if (s.chosen > 0)
              (s.pdf, [for (var i = 0; i < s.previews.length; i++) if (!s.skipped.contains(i)) i]),
        ],
        at: switch (_place) {
          _Place.start => 0,
          _Place.after => _after,
          _Place.end => widget.doc.pages.length,
        },
      ));

  @override
  Widget build(BuildContext context) {
    final pages = widget.doc.pages;
    final muted = TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant);

    return AppScaffold(
      appBar: AppBar(title: const Text('Add pages')),
      extendBody: true,
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Glass(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: FilledButton(
              onPressed: _loading || _count == 0 ? null : _done,
              child: Text(
                _loading
                    ? 'Reading the pages…'
                    : _count == 0
                        ? 'Select pages to add'
                        : 'Add ${countPages(_count)}',
              ),
            ),
          ),
        ),
      ),
      body: CustomScrollView(
        slivers: [
          if (pages.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              sliver: SliverList.list(
                children: [
                  const SectionTitle('Where to add them'),
                  SegmentedButton<_Place>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: _Place.start, label: Text('At the start', textAlign: TextAlign.center)),
                      ButtonSegment(value: _Place.after, label: Text('After a page', textAlign: TextAlign.center)),
                      ButtonSegment(value: _Place.end, label: Text('At the end', textAlign: TextAlign.center)),
                    ],
                    selected: {_place},
                    onSelectionChanged: (v) => setState(() => _place = v.single),
                  ),
                  if (_place == _Place.after) ...[
                    const SizedBox(height: 12),
                    Text('After page $_after of "${widget.doc.name}"', style: muted),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 132,
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        itemCount: pages.length,
                        itemBuilder: (context, i) => Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: SizedBox(
                            width: 84,
                            child: _Tile(
                              number: i + 1,
                              label: 'After page ${i + 1}',
                              selected: _after == i + 1,
                              onTap: () => setState(() => _after = i + 1),
                              child: PaperPreview(
                                page: pages[i],
                                pageSize: widget.doc.pageSize,
                                orientation: widget.doc.orientation,
                                width: 70,
                                maxHeight: 92,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          for (final source in _sources) ...[
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
              sliver: SliverToBoxAdapter(
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            source.pdf.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(
                            source.failed
                                ? 'This file could not be read as a PDF. It may be damaged or password protected.'
                                : '${source.chosen} of ${countPages(source.previews.length)} selected',
                            style: muted,
                          ),
                        ],
                      ),
                    ),
                    if (source.previews.isNotEmpty)
                      TextButton(
                        onPressed: () => setState(() {
                          source.skipped.isEmpty
                              ? source.skipped.addAll(Iterable.generate(source.previews.length))
                              : source.skipped.clear();
                        }),
                        child: Text(source.skipped.isEmpty ? 'Unselect all' : 'Select all'),
                      ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 140,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 0.68,
                ),
                itemCount: source.previews.length,
                itemBuilder: (context, i) => _Tile(
                  number: i + 1,
                  label: 'Page ${i + 1}',
                  selected: !source.skipped.contains(i),
                  checkbox: true,
                  onTap: () => setState(() {
                    if (!source.skipped.remove(i)) source.skipped.add(i);
                  }),
                  child: Image.memory(source.previews[i], fit: BoxFit.contain, gaplessPlayback: true),
                ),
              ),
            ),
          ],
          if (_loading)
            const SliverToBoxAdapter(
              child: Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
            ),
          // Room to scroll clear of the floating button.
          SliverToBoxAdapter(child: SizedBox(height: 110 + MediaQuery.paddingOf(context).bottom)),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.number,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.child,
    this.checkbox = false,
  });

  final int number;
  final String label;
  final bool selected, checkbox;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            border: Border.all(color: selected ? scheme.primary : Colors.transparent, width: 2),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Stack(
            children: [
              Column(
                children: [
                  Expanded(
                    child: Center(
                      child: Opacity(opacity: selected || !checkbox ? 1 : 0.45, child: child),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text('$number', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                ],
              ),
              if (checkbox)
                Positioned(
                  top: 2,
                  right: 2,
                  child: Icon(
                    selected ? Icons.check_circle : Icons.radio_button_unchecked,
                    color: selected ? scheme.primary : scheme.outline,
                    size: 24,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
